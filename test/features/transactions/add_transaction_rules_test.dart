import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/money.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/transactions/data/models/template_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/template_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/providers/template_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/transaction_providers.dart';
import 'package:ledger/features/transactions/presentation/screens/add_transaction_screen.dart';

/// 记账页的三条「填完就该收手」的规则（V4 修正批）。
///
/// 这三条都很小，但每一条漏掉都会留下一个具体的坏体验：
/// 1. 切到转账还挂着项目归属 —— 流水里看得见、项目视图里查不到；
/// 2. 套完模板键盘还张着 —— 挡住了刚被填满的那几个字段；
/// 3. 点联想词光标跳到开头 —— 接着打一个字就跑到最前面去。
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
          home: const AddTransactionScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('切到转账时清掉项目归属', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 先造一个项目，再让记账页带着它进来（等同从项目详情页点「记一笔」）。
    await ProjectDao(database: database).insert(
      ProjectModel.create(name: '市集摆摊', initialInvestment: 1000),
    );
    final ProjectModel project =
        (await ProjectDao(database: database).getActive()).single;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: AddTransactionScreen(initialProjectId: project.id),
        ),
      ),
    );
    await settle(tester);

    // 锁定态：入口决定归属，界面上只读展示项目名。
    expect(
      find.byKey(const ValueKey<String>('add-tx-locked-project')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('tx-type-transfer')));
    await settle(tester);

    // 转账的语义里没有「归属」：清掉之后锁定胶囊也不该再出现。
    expect(
      find.byKey(const ValueKey<String>('add-tx-locked-project')),
      findsNothing,
      reason: '转账不该带着项目归属',
    );
  });

  testWidgets('套用模板后收起数字键盘', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await TemplateDao(database: database).insert(
      TemplateModel.create(name: '进货', type: TransactionType.expense),
    );
    await container.read(templateListProvider.future);

    await tester.pumpWidget(wrap());
    await settle(tester);

    // 先把键盘摊开：这是用户真正记账时的第一动作。
    await tester.tap(find.byKey(const ValueKey<String>('amount-bar')));
    await settle(tester);
    expect(
      tester
          .widget<AnimatedOpacity>(
              find.byKey(const ValueKey<String>('add-tx-pad-dim')))
          .opacity,
      1.0,
    );

    // 键盘展开时内容区会被滚到备注那一端（[_revealNoteAfterPad]），
    // 模板条被顶出视口。用户真实路径是往回滚一下再点模板。
    await tester.drag(
      find.byKey(const ValueKey<String>('add-tx-note-field')),
      const Offset(0, 400),
    );
    await settle(tester);
    await tester.drag(
        find.byType(SingleChildScrollView).first, const Offset(0, 600));
    await settle(tester);

    final Finder chip = find.text('进货');
    expect(chip.hitTestable(), findsOneWidget, reason: '滚回顶部后模板条要能点');
    await tester.tap(chip);
    await settle(tester);

    // 模板一次填完一整组字段，下一步是核对 —— 键盘必须让开。
    expect(
      tester
          .widget<AnimatedOpacity>(
              find.byKey(const ValueKey<String>('add-tx-pad-dim')))
          .opacity,
      0.0,
      reason: '套完模板还张着键盘，等于把刚填好的字段挡住',
    );
  });

  testWidgets('点备注联想：填进去、光标在末尾', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 联想词来自「最近用过的备注」，所以先记两笔带同样备注的支出。
    // 流水必须挂账户：DAO 会拒绝没有账户的非转账交易。
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '现金', balanceCents: 0, createdAt: 1),
    );
    await CategoryDao(database: database).insert(
      const CategoryModel(
        id: 'cat-food',
        name: '餐饮',
        type: CategoryType.expense,
      ),
    );
    final TransactionDao dao = TransactionDao(database: database);
    for (int i = 0; i < 2; i++) {
      await dao.insertTransaction(
        TransactionModel.createFromCents(
          id: 'tx-' + i.toString(),
          amountCents: 32000,
          type: TransactionType.expense,
          categoryId: 'cat-food',
          accountId: 'acc-a',
          note: '夜市摊位',
          date: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    await container.read(transactionListNotifierProvider.future);

    await tester.pumpWidget(wrap());
    await settle(tester);

    final Finder suggest =
        find.byKey(const ValueKey<String>('add-tx-note-suggest-夜市摊位'));
    expect(suggest, findsOneWidget);

    await tester.tap(suggest);
    await settle(tester);

    final TextField field = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('add-tx-note-field')),
    );
    expect(field.controller!.text, '夜市摊位');
    expect(
      field.controller!.selection.baseOffset,
      '夜市摊位'.length,
      reason: '光标要落在末尾，接着打字才不会被丢到开头',
    );
  });

  testWidgets('类型条切档走 motionFast，不再写死 140ms', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(wrap());
    await settle(tester);

    final AnimatedContainer bar = tester.widget<AnimatedContainer>(
      find
          .descendant(
            of: find.byKey(const ValueKey<String>('tx-type-expense')),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    expect(bar.duration, AppTheme.motionFast);
  });

  testWidgets('草稿确认的合计走整数分格式化，大额也不丢精度', (WidgetTester tester) async {
    // 这里只钉格式化本身：/100 转 double 在 ￥90,071,992.54 以上开始丢位，
    // 而 Money.formatCents 是纯整数运算。
    expect(Money.formatCents(9007199254), '90071992.54');
    expect(Money.formatCents(350000), '3500.00');
  });

  /// V5 二②：日期挪到类型条同一行的右侧。
  ///
  /// 原来它在 AppBar 右上角，和「支出 / 收入 / 转账」隔着整个标题栏；
  /// 而这三档和日期是同一次决定 —— 记昨天那笔时手会先点类型再回头找日期。
  testWidgets('日期胶囊和类型条排在同一行，且整页只有一处', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(wrap());
    await settle(tester);

    final Finder date = find.byKey(const ValueKey<String>('add-tx-date'));
    expect(date, findsOneWidget);

    final double dateDy = tester.getCenter(date).dy;
    for (final String type in <String>['expense', 'income', 'transfer']) {
      final double dy =
          tester.getCenter(find.byKey(ValueKey<String>('tx-type-' + type))).dy;
      expect(
        (dy - dateDy).abs(),
        lessThan(2),
        reason: '日期和类型条必须在一条水平线上，差 ' + (dy - dateDy).toString(),
      );
    }
  });
}
