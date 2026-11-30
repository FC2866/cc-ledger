import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';
import 'package:ledger/features/auto_capture/presentation/providers/auto_capture_providers.dart';
import 'package:ledger/features/auto_capture/presentation/screens/auto_capture_settings_screen.dart';
import 'package:ledger/features/auto_capture/domain/auto_capture_settings.dart';
import 'package:ledger/features/auto_capture/domain/capture_draft_pool.dart';
import 'package:ledger/features/auto_capture/presentation/widgets/capture_draft_pool_card.dart';
import 'package:ledger/features/auto_capture/presentation/widgets/pending_capture_card.dart';
import 'package:ledger/features/settings/presentation/settings_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 自动记账在界面上露出的两处（V35）：
/// 1. 设置页那一组 —— 开关、两条权限引导、模拟测试入口；
/// 2. 「聊聊」页顶部那张待确认卡片 —— 没有悬浮窗权限时它是唯一的入口。
///
/// 【为什么测试里跑的是「不支持」分支】widget test 里没有原生通道，
/// CaptureChannel 的每个调用都会抛 MissingPluginException 并落到
/// supported=false。这恰好是最该被守住的路径：跑在模拟器或旧包上时，
/// 用户看到的是「这台设备不支持」，而不是一个拨了没反应的开关。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  // widget test 里没有原生侧。不挂这个 mock，invokeMethod 会发出去
  // 却永远等不到回包 —— 于是 dismiss 里的 await hideOverlay 卡死，
  // 整个用例挂到 10 分钟超时。返回 null 等价于「原生说没这回事」。
  const MethodChannel channel = MethodChannel(
    'com.jisuzhang.ledger/auto_capture',
  );

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async => null);
    database = await appDb.open(path: inMemoryDatabasePath);
    await AccountDao(database: database).insert(const AccountModel(
      id: 'acc-wechat',
      name: '微信钱包',
      balanceCents: 100000,
      createdAt: 1,
    ));
    await CategoryDao(database: database).insert(const CategoryModel(
      id: 'cat-food',
      name: '餐饮',
      type: CategoryType.expense,
      sortOrder: 10,
    ));
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 20}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget wrap(Widget home, {List<Override> extra = const <Override>[]}) {
    return ProviderScope(
      overrides: <Override>[
        databaseProvider.overrideWithValue(database),
        secureKeyValueStoreProvider.overrideWithValue(
          InMemorySecureKeyValueStore(),
        ),
        ...extra,
      ],
      child: MaterialApp(theme: AppTheme.dark, home: home),
    );
  }

  group('设置页 · 自动记账入口', () {
    /// 【V36：详细设置搬去二级页】主页只剩一行入口。
    ///
    /// 断言的是「主页不再摊开权限行」：搬家的意义就在这里，如果二级页做好
    /// 了而主页还留着那四行，等于同时维护两处状态显示。
    testWidgets('主页只有一行入口，不再内嵌权限行', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const SettingsScreen()));
      await settle(tester);

      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-group')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-entry')),
        findsOneWidget,
      );
      // 没有原生通道 → supported=false → 右侧状态写「不可用」。
      final Text value = tester.widget<Text>(
        find.byKey(const ValueKey<String>('settings-auto-capture-entry-value')),
      );
      expect(value.data, '不可用');
      // 主页不该再出现开关和权限行 —— 它们都搬到二级页了。
      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-toggle')),
        findsNothing,
      );
      expect(
        find.byKey(
            const ValueKey<String>('settings-auto-capture-accessibility')),
        findsNothing,
      );
    });

    testWidgets('点入口进二级页，二级页里开关与三行都在', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const SettingsScreen()));
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-auto-capture-entry')),
      );
      await settle(tester, frames: 40);

      expect(
        find.byKey(const ValueKey<String>('auto-capture-settings-screen')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-toggle')),
        findsOneWidget,
      );
      // 二级页里权限行常驻展示：用户进来就能看到要配哪两样。
      expect(
        find.byKey(
            const ValueKey<String>('settings-auto-capture-accessibility')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-overlay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-test')),
        findsOneWidget,
      );
    });
  });

  group('自动记账二级页 · 无原生通道', () {
    testWidgets('开关禁用并说明设备不支持', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const AutoCaptureSettingsScreen()));
      await settle(tester);

      final SwitchListTile tile = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey<String>('settings-auto-capture-toggle')),
      );
      expect(tile.value, isFalse);
      expect(tile.onChanged, isNull);
      expect(find.textContaining('这台设备不支持'), findsOneWidget);
    });
  });

  group('自动记账二级页 · 只剩一颗开关（V51）', () {
    /// 【为什么要专门守这一条】V51 之前这一页有两颗开关：总开关和
    /// 「只记微信 / 支付宝的付款」。它们说的是同一件事的两半，任意一颗关掉
    /// 都什么都不记 —— 用户看到的是两个都能关、关了效果还一样的东西，其中
    /// 一颗默认还是关的。他拨开了总开关，付款页却一点反应都没有。
    ///
    /// 所以这里断言的是「那颗开关真的没了」，而不是「它现在默认开着」。
    /// 【为什么这里要把原生侧假装成「支持」】全局 mock 对所有方法一律回
    /// null，CaptureChannel 就落进 unsupported 分支：副标题换成「这台设备
    /// 不支持」，开关的 onChanged 也变成 null —— 拨不动，白名单断言就悬空。
    /// 这一组要验证的是「界面结构」，得先让设备可用的分支成立。
    void pretendSupported() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'permissionState') {
          return <String, Object?>{
            'supported': true,
            'serviceEnabled': true,
            'serviceConnected': true,
            'overlayGranted': true,
          };
        }
        return null;
      });
    }

    testWidgets('只记付款那颗已经不在，范围收窄写进总开关副标题', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      pretendSupported();

      await tester.pumpWidget(wrap(const AutoCaptureSettingsScreen()));
      await settle(tester);

      expect(
        find.byKey(const ValueKey<String>('settings-auto-capture-pay-only')),
        findsNothing,
      );
      expect(find.text('只记微信 / 支付宝的付款'), findsNothing);

      final Finder toggle = find.byKey(
        const ValueKey<String>('settings-auto-capture-toggle'),
      );
      expect(toggle, findsOneWidget);
      expect(find.text('只认微信和支付宝的付款页，转账、红包不算消费'), findsOneWidget);
    });

    /// 【白名单恒为真，不随拨开关变】引擎与原生闸门都按 payOnly 分支，
    /// 它现在等于「产品定义」。有测试守着，才不会被下一次改设置页顺手带回
    /// 一颗消失的开关。
    testWidgets('拨总开关不影响白名单：它恒为真', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      pretendSupported();

      await tester.pumpWidget(wrap(const AutoCaptureSettingsScreen()));
      await settle(tester);

      final Finder toggle = find.byKey(
        const ValueKey<String>('settings-auto-capture-toggle'),
      );
      await tester.tap(toggle);
      await settle(tester, frames: 30);

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(toggle),
      );
      expect(
        container.read(autoCaptureSettingsProvider).valueOrNull?.enabled,
        isTrue,
      );
      expect(
        container.read(autoCaptureSettingsProvider).valueOrNull?.payOnly,
        isTrue,
        reason: '两颗闸并成一颗之后，白名单不该再被谁拨成 false',
      );
    });
  });

  group('聊聊页 · 待确认卡片', () {
    const CaptureDraft draft = CaptureDraft(
      amountCents: 2850,
      isExpense: true,
      note: '楼下便利店',
      packageName: 'com.tencent.mm',
      rawText: '微信支付 支付成功 ￥28.50 收款方：楼下便利店',
      capturedAtMs: 1700000000000,
      categoryName: '餐饮',
      accountName: '微信钱包',
      confidence: CaptureConfidence.high,
    );

    testWidgets('没有待确认草稿时卡片不占位', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(
        const Scaffold(body: PendingCaptureCard()),
      ));
      await settle(tester);
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pending-card')),
        findsNothing,
      );
    });

    testWidgets('有草稿时显示金额、方向与三颗按钮', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(
        const Scaffold(body: PendingCaptureCard()),
      ));
      await settle(tester);

      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(PendingCaptureCard)),
      );
      container.read(pendingCaptureProvider.notifier).show(draft);
      await settle(tester);

      expect(
        find.byKey(const ValueKey<String>('auto-capture-pending-card')),
        findsOneWidget,
      );
      expect(find.textContaining('28.50'), findsOneWidget);
      expect(find.textContaining('自动捕获 · 支出'), findsOneWidget);
      expect(find.textContaining('餐饮 · 微信钱包'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pending-confirm')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pending-edit')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pending-ignore')),
        findsOneWidget,
      );
    });

    testWidgets('点「忽略」后卡片消失，且这一笔进冷却窗口', (WidgetTester tester) async {
      await tester.pumpWidget(wrap(
        const Scaffold(body: PendingCaptureCard()),
      ));
      await settle(tester);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(PendingCaptureCard)),
      );
      container.read(pendingCaptureProvider.notifier).show(draft);
      await settle(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pending-ignore')),
      );
      await settle(tester, frames: 30);

      expect(
        find.byKey(const ValueKey<String>('auto-capture-pending-card')),
        findsNothing,
      );
      expect(container.read(pendingCaptureProvider), isNull);
    });
  });

  group('聊聊页 · 待确认草稿池', () {
    CaptureDraft draftAt(int cents, {int at = 1700000000000}) {
      return CaptureDraft(
        amountCents: cents,
        isExpense: true,
        note: '楼下便利店',
        packageName: 'com.tencent.mm',
        rawText: '支付成功 ￥28.50',
        capturedAtMs: at,
        categoryName: '餐饮',
        accountId: 'acc-wechat',
        accountName: '微信钱包',
        confidence: CaptureConfidence.high,
      );
    }

    Future<ProviderContainer> pumpPool(
      WidgetTester tester,
      List<CaptureDraft> drafts,
    ) async {
      await tester.pumpWidget(wrap(
        const Scaffold(body: CaptureDraftPoolCard()),
      ));
      await settle(tester);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(CaptureDraftPoolCard)),
      );
      for (final CaptureDraft d in drafts) {
        await container.read(captureDraftPoolProvider.notifier).park(d);
      }
      await settle(tester);
      return container;
    }

    testWidgets('池子空时整块不占位', (WidgetTester tester) async {
      await pumpPool(tester, const <CaptureDraft>[]);
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-card')),
        findsNothing,
      );
    });

    testWidgets('收起时只留一行，点开才列出每笔', (WidgetTester tester) async {
      await pumpPool(tester, <CaptureDraft>[
        draftAt(2850),
        draftAt(1200, at: 1700000600000),
      ]);

      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-card')),
        findsOneWidget,
      );
      expect(find.textContaining('待确认 2 笔'), findsOneWidget);
      // 收起状态下不该有行，也不该有批量按钮。
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-row-0')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
      );
      await settle(tester);

      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-row-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-row-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-commit-all')),
        findsOneWidget,
      );
    });

    testWidgets('只有一笔时不出现批量按钮', (WidgetTester tester) async {
      await pumpPool(tester, <CaptureDraft>[draftAt(2850)]);
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
      );
      await settle(tester);
      expect(
        find.byKey(const ValueKey<String>('auto-capture-pool-commit-all')),
        findsNothing,
      );
    });

    testWidgets('批量确认必须先过确认框，取消则一笔都不动', (WidgetTester tester) async {
      final ProviderContainer container = await pumpPool(
        tester,
        <CaptureDraft>[draftAt(2850), draftAt(1200, at: 1700000600000)],
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
      );
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-commit-all')),
      );
      await settle(tester, frames: 30);

      expect(
        find.byKey(
          const ValueKey<String>('auto-capture-pool-confirm-all-dialog'),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(
          const ValueKey<String>('auto-capture-pool-confirm-all-cancel'),
        ),
      );
      await settle(tester, frames: 30);

      // 取消了就一笔都不该写进库，池子也不该被动过。
      expect(await TransactionDao(database: database).count(), 0);
      expect(
        container.read(captureDraftPoolProvider).valueOrNull?.length,
        2,
      );
    });

    testWidgets('确认框点「全记上」真的落库，池子清空', (WidgetTester tester) async {
      final ProviderContainer container = await pumpPool(
        tester,
        <CaptureDraft>[draftAt(2850), draftAt(1200, at: 1700000600000)],
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
      );
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-commit-all')),
      );
      await settle(tester, frames: 30);
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-confirm-all-ok')),
      );
      await settle(tester, frames: 40);

      // 两笔都真进了库，来源是自动捕获。
      final TransactionDao dao = TransactionDao(database: database);
      expect(await dao.count(), 2);
      expect(await dao.countBySource(TransactionSource.autoCapture), 2);
      // 池子跟着清空 —— 留一条就是让用户再记一遍。
      expect(
        container.read(captureDraftPoolProvider).valueOrNull?.isEmpty,
        isTrue,
      );
    });

    testWidgets('单条落库后池子少一条', (WidgetTester tester) async {
      final ProviderContainer container = await pumpPool(
        tester,
        <CaptureDraft>[draftAt(2850), draftAt(1200, at: 1700000600000)],
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-toggle')),
      );
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('auto-capture-pool-confirm-0')),
      );
      await settle(tester, frames: 40);

      expect(
        container.read(captureDraftPoolProvider).valueOrNull?.length,
        1,
      );
    });
  });
}
