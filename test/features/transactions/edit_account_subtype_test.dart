import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/domain/account_subtype.dart';
import 'package:ledger/features/transactions/presentation/edit_account_dialog.dart';

/// 账户编辑弹窗的子类型（V9 三）。
///
/// 两条界面规矩：
/// 1. 只有信用卡才出现「信用额度」输入框 —— 现金账户问额度是噪音；
/// 2. 额度写回的是整数分，用户打「20000」得到 2000000 分，不是 20000.0。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    await AccountDao(database: database).insert(const AccountModel(
      id: 'acc-a',
      name: '招商银行',
      balanceCents: 0,
      createdAt: 1,
    ));
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> openDialog(
    WidgetTester tester, {
    AccountModel? account,
  }) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      EditAccountDialog.show(context, account: account),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  Future<AccountModel> readAccount() async {
    final List<AccountModel> all =
        await AccountDao(database: database).getAll();
    return all.firstWhere((AccountModel a) => a.id == 'acc-a');
  }

  testWidgets('五个子类型都在，默认选中现金', (WidgetTester tester) async {
    await openDialog(tester);

    expect(find.byKey(const ValueKey<String>('edit-account-dialog')),
        findsOneWidget);
    for (final AccountSubtype s in AccountSubtype.values) {
      expect(
        find.byKey(ValueKey<String>('edit-account-subtype-' + s.value)),
        findsOneWidget,
        reason: s.label + ' 应该能选',
      );
    }
    // 现金不是信用卡，额度输入框不该出现。
    expect(find.byKey(const ValueKey<String>('edit-account-credit-field')),
        findsNothing);
  });

  testWidgets('选信用卡才出现额度输入框', (WidgetTester tester) async {
    await openDialog(tester);

    await tester
        .tap(find.byKey(const ValueKey<String>('edit-account-subtype-credit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('edit-account-credit-field')),
        findsOneWidget);
    expect(find.textContaining('不计入净资产'), findsOneWidget);
  });

  testWidgets('保存后子类型与额度都写进库，额度按分存', (WidgetTester tester) async {
    await openDialog(tester, account: await readAccount());

    await tester
        .tap(find.byKey(const ValueKey<String>('edit-account-subtype-credit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('edit-account-credit-field')),
      '20000',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('edit-account-save')));
    await tester.pumpAndSettle();

    final AccountModel saved = await readAccount();
    expect(saved.subtype, AccountSubtype.credit);
    expect(saved.creditLimitCents, 2000000);
    expect(saved.hasCreditLimit, isTrue);
  });

  testWidgets('额度填了非数字时拦下，不写库', (WidgetTester tester) async {
    await openDialog(tester, account: await readAccount());

    await tester
        .tap(find.byKey(const ValueKey<String>('edit-account-subtype-credit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('edit-account-credit-field')),
      '两万',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('edit-account-save')));
    await tester.pumpAndSettle();

    expect(find.text('填一个金额，比如 20000'), findsOneWidget);
    // 弹窗还开着，库里没动。
    expect(find.byKey(const ValueKey<String>('edit-account-dialog')),
        findsOneWidget);
    final AccountModel saved = await readAccount();
    expect(saved.subtype, AccountSubtype.cash);
    expect(saved.creditLimitCents, 0);
  });

  testWidgets('从信用卡改回现金：额度归零，不留在库里', (WidgetTester tester) async {
    await AccountDao(database: database)
        .setSubtype('acc-a', AccountSubtype.credit);
    await AccountDao(database: database).setCreditLimit('acc-a', 500000);
    await openDialog(tester, account: await readAccount());

    expect(find.byKey(const ValueKey<String>('edit-account-credit-field')),
        findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey<String>('edit-account-subtype-cash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('edit-account-credit-field')),
        findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('edit-account-save')));
    await tester.pumpAndSettle();

    final AccountModel saved = await readAccount();
    expect(saved.subtype, AccountSubtype.cash);
    expect(saved.creditLimitCents, 0);
  });
}
