import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/settings/presentation/csv_import_screen.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/snapshot_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// CSV 导入页（V10 二）。
///
/// 断言的重点不是像素，而是「点下去之前用户已经知道会发生什么」：
/// 预检数字、问题行、没有可导入行时按钮是灰的。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 8}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: CsvImportScreen()),
      ),
    );
    await settle(tester);
  }

  /// 把一段文本放进剪贴板，再点「粘贴」。
  Future<void> pasteAndPreview(WidgetTester tester, String text) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform,
            (MethodCall call) async {
      if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': text};
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.tap(find.byKey(const ValueKey<String>('csv-import-paste')));
    await settle(tester, frames: 16);
  }

  String header() => '"日期","时间","类型","金额(元)","分类","账户","转入账户",'
      '"归属","备注","标签","来源"';

  testWidgets('打开时是空态，两个入口都在', (WidgetTester tester) async {
    await pumpScreen(tester);
    expect(find.byKey(const ValueKey<String>('csv-import-screen')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('csv-import-idle')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('csv-import-paste')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('csv-import-pick')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('csv-import-plan')), findsNothing);
  });

  testWidgets('粘贴一段能用的 CSV 后给出预检数字', (WidgetTester tester) async {
    await CategoryDao(database: database).insert(
      CategoryModel.create(name: '餐饮', type: CategoryType.expense),
    );
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","餐饮","招商银行","","个人日常","午饭","","手动"',
        ].join('\r\n'));

    expect(
        find.byKey(const ValueKey<String>('csv-import-plan')), findsOneWidget);
    expect(find.text('1 笔'), findsOneWidget);
    expect(find.text('￥35.00'), findsOneWidget);
    expect(find.text('导入这 1 笔'), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('csv-import-issues')), findsNothing);
  });

  testWidgets('有问题行时单独列出来，且不阻止其余行导入', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-13-01","08:15","支出","35.00","","招商银行","","","","",""',
          '"2026-11-29","08:15","支出","20.00","","招商银行","","","","",""',
        ].join('\r\n'));

    expect(find.byKey(const ValueKey<String>('csv-import-issues')),
        findsOneWidget);
    expect(find.textContaining('日期读不出来'), findsOneWidget);
    expect(find.text('导入这 1 笔'), findsOneWidget);
  });

  testWidgets('一行都进不来时按钮是灰的', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-13-01","08:15","支出","35.00","","招商银行","","","","",""',
        ].join('\r\n'));

    expect(find.text('没有可导入的行'), findsOneWidget);
    final FilledButton button = tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('csv-import-execute')),
    );
    expect(button.onPressed, isNull);
  });

  /// 点执行 → 在确认框里按「写入」。
  Future<void> executeAndConfirm(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('csv-import-execute')));
    await settle(tester, frames: 10);
    await tester
        .tap(find.byKey(const ValueKey<String>('csv-import-confirm-ok')));
    await settle(tester, frames: 24);
  }

  testWidgets('点导入先弹确认框，写清笔数与「不能撤销」', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","","招商银行","","","午饭","","手动"',
        ].join('\r\n'));

    await tester.tap(find.byKey(const ValueKey<String>('csv-import-execute')));
    await settle(tester, frames: 10);

    expect(find.byKey(const ValueKey<String>('csv-import-confirm-dialog')),
        findsOneWidget);
    expect(find.textContaining('即将写入 1 笔流水'), findsOneWidget);
    expect(find.textContaining('不能撤销'), findsOneWidget);
    // 还没按「写入」，库里不能有东西。
    expect(await TransactionDao(database: database).count(), 0);
  });

  testWidgets('确认框里按「再想想」不会写库', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","","招商银行","","","午饭","","手动"',
        ].join('\r\n'));

    await tester.tap(find.byKey(const ValueKey<String>('csv-import-execute')));
    await settle(tester, frames: 10);
    await tester
        .tap(find.byKey(const ValueKey<String>('csv-import-confirm-cancel')));
    await settle(tester, frames: 10);

    expect(await TransactionDao(database: database).count(), 0);
    // 预检卡还在：用户只是暂时不动手，不该把已经算好的结果丢掉。
    expect(
        find.byKey(const ValueKey<String>('csv-import-plan')), findsOneWidget);
  });

  testWidgets('点导入后真的写进库，界面回到空态', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","","招商银行","","","午饭","","手动"',
        ].join('\r\n'));

    await executeAndConfirm(tester);

    expect(await TransactionDao(database: database).count(), 1);
    expect(
        find.byKey(const ValueKey<String>('csv-import-idle')), findsOneWidget);
  });

  testWidgets('默认勾选先存快照：导入之后库里多一份导入前快照', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","","招商银行","","","午饭","","手动"',
        ].join('\r\n'));

    await executeAndConfirm(tester);

    final List<Map<String, Object?>> snapshots =
        await database.query('snapshots');
    expect(snapshots.length, 1);
    expect(snapshots.first['reason'], kSnapshotReasonBeforeImport);
    // 快照里记的必须是「导入前」的状态：0 笔流水。
    final String payload = snapshots.first['payload'] as String;
    expect(payload.contains('"transactions":[]'), isTrue);
    expect(await TransactionDao(database: database).count(), 1);
  });

  testWidgets('取消勾选则不存快照，只写流水', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","","招商银行","","","午饭","","手动"',
        ].join('\r\n'));

    await tester.tap(find.byKey(const ValueKey<String>('csv-import-execute')));
    await settle(tester, frames: 10);
    await tester
        .tap(find.byKey(const ValueKey<String>('csv-import-confirm-snapshot')));
    await settle(tester, frames: 6);
    await tester
        .tap(find.byKey(const ValueKey<String>('csv-import-confirm-ok')));
    await settle(tester, frames: 24);

    expect(await database.query('snapshots'), isEmpty);
    expect(await TransactionDao(database: database).count(), 1);
  });

  testWidgets('缺分类时预检里写清要新建哪几个', (WidgetTester tester) async {
    await pumpScreen(tester);
    await pasteAndPreview(
        tester,
        <String>[
          header(),
          '"2026-11-29","08:15","支出","35.00","夜宵","招商银行","","","","",""',
        ].join('\r\n'));

    expect(find.text('要新建分类'), findsOneWidget);
    expect(find.text('夜宵'), findsOneWidget);
  });
}
