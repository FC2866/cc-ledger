import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/app/theme_mode_provider.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:ledger/features/dashboard/presentation/widgets/profile_drawer.dart';

/// 指令 21：首页顶栏收敛 + 左侧抽屉。
///
/// 守三条线：
/// 1. 顶栏只剩一个头像入口 —— 六个图标并排挤在标题右侧，会让「记账」两个字
///    看起来像一堆按钮的注脚；
/// 2. 抽屉宽度是屏宽的 66% 且不超过 320：太宽等于换页，太窄放不下六个汉字；
/// 3. 六个入口全部可达，且点完抽屉会先关再跳 —— 顺序反了会出现两层动画叠加。
///
/// 数据库用 NoIsolate 的 ffi 工厂：testWidgets 的 FakeAsync 等不到独立
/// isolate 里的真实 I/O。

Future<void> _settle(WidgetTester tester, {int frames = 16}) async {
  for (int i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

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

  Future<void> pumpDashboard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(theme: AppTheme.dark, home: const DashboardScreen()),
      ),
    );
    await _settle(tester);
  }

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('dashboard-avatar')));
    await _settle(tester);
  }

  group('首页顶栏', () {
    testWidgets('顶栏只留头像入口，旧的六个图标全部撤走', (WidgetTester tester) async {
      await pumpDashboard(tester);

      expect(
        find.byKey(const ValueKey<String>('dashboard-avatar')),
        findsOneWidget,
      );
      // 这六个 key 曾经是顶栏上的 IconButton。它们现在只能在抽屉里出现，
      // 而且换了名字 —— 顶栏上残留任何一个都说明收敛没做干净。
      for (final String legacy in <String>[
        'dashboard-settings',
        'dashboard-today',
        'dashboard-accounts',
        'dashboard-projects',
        'dashboard-backup-sync',
        'dashboard-all-transactions',
      ]) {
        expect(
          find.byKey(ValueKey<String>(legacy)),
          findsNothing,
          reason: '顶栏还留着 $legacy',
        );
      }
      // 标题与记账 FAB 不能跟着一起被删掉。
      expect(find.text('记账'), findsWidgets);
      expect(
          find.byKey(const ValueKey<String>('dashboard-add')), findsOneWidget);
    });

    testWidgets('点头像打开左侧抽屉，宽度是屏宽 66% 且不超过 320', (
      WidgetTester tester,
    ) async {
      await pumpDashboard(tester);
      expect(
        find.byKey(const ValueKey<String>('profile-drawer')),
        findsNothing,
        reason: '抽屉默认必须是关的',
      );

      await openDrawer(tester);

      final Finder drawer =
          find.byKey(const ValueKey<String>('profile-drawer'));
      expect(drawer, findsOneWidget);

      final double width = tester.getSize(drawer).width;
      // 390 * 0.66 = 257.4；上限 320 在手机屏上碰不到，但不能没有。
      expect(width, closeTo(390 * 0.66, 1.0));
      expect(width, lessThanOrEqualTo(320.0));

      // 抽屉必须贴左边：x 为 0 才算「左侧半屏」。
      expect(tester.getTopLeft(drawer).dx, 0.0);
    });

    testWidgets('抽屉宽度在窄屏上跟着屏宽缩，不会撑破 320x480', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const DashboardScreen(),
          ),
        ),
      );
      await _settle(tester);
      await openDrawer(tester);

      expect(tester.takeException(), isNull);
      final double width = tester
          .getSize(find.byKey(const ValueKey<String>('profile-drawer')))
          .width;
      expect(width, closeTo(320 * 0.66, 1.0));
      expect(width, lessThan(320.0), reason: '窄屏上抽屉不能占满整屏');
    });
  });

  group('抽屉入口', () {
    testWidgets('一级入口收拢，结构配置归到「账本设置」一页', (WidgetTester tester) async {
      await pumpDashboard(tester);
      await openDrawer(tester);

      // V5 一①：分类 / 账户 / 项目三个结构入口不再平铺在抽屉里 ——
      // 它们是「一年改三次」的事，却和「流水明细」这种每天点的东西
      // 挤在同一组，于是高频动作得先扫过三个低频项才找到。
      // 现在它们统一收进「账本设置」二级页（key 沿用原来的，
      // 那一页里的三行仍然叫 drawer-categories / drawer-accounts /
      // drawer-projects，断言的语义没变，只是位置深了一层）。
      // V20：抽屉只留 tab 到不了的入口。宫格四块 + 云同步一行。
      for (final String itemKey in <String>[
        'drawer-recurring',
        'drawer-drafts',
        'drawer-snapshots',
        'drawer-ledger-settings',
        'drawer-backup-sync',
      ]) {
        expect(
          find.byKey(ValueKey<String>(itemKey)),
          findsOneWidget,
          reason: '缺少入口 $itemKey',
        );
      }
      expect(find.text('记账'), findsWidgets);
      expect(find.text('账本设置'), findsWidgets);
      expect(find.text('云同步'), findsOneWidget);
      // 「其他」这一组随通用设置一起撤走，分组标签不该剩一个空壳。
      expect(find.text('其他'), findsNothing);

      // 结构入口必须已经不在抽屉这一层。
      for (final String gone in <String>[
        'drawer-categories',
        'drawer-accounts',
        'drawer-projects',
      ]) {
        expect(
          find.byKey(ValueKey<String>(gone)),
          findsNothing,
          reason: gone + ' 应该收进账本设置页',
        );
      }
    });

    testWidgets('账本设置页里三行结构入口都在，且能进分类页', (WidgetTester tester) async {
      await pumpDashboard(tester);
      await openDrawer(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('drawer-ledger-settings')),
      );
      await _settle(tester);

      expect(
        find.byKey(const ValueKey<String>('ledger-settings-screen')),
        findsOneWidget,
      );
      for (final String itemKey in <String>[
        'drawer-categories',
        'drawer-accounts',
        'drawer-projects',
        'drawer-recurring',
      ]) {
        expect(
          find.byKey(ValueKey<String>(itemKey)),
          findsOneWidget,
          reason: '账本设置页缺少 ' + itemKey,
        );
      }

      await tester.tap(find.byKey(const ValueKey<String>('drawer-categories')));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('category-manage-screen')),
        findsOneWidget,
      );
    });

    testWidgets('点「账本设置」先关抽屉再进二级页', (WidgetTester tester) async {
      await pumpDashboard(tester);
      await openDrawer(tester);

      await tester.tap(
        find.byKey(const ValueKey<String>('drawer-ledger-settings')),
      );
      await _settle(tester);

      expect(
        find.byKey(const ValueKey<String>('ledger-settings-screen')),
        findsOneWidget,
      );
      // 抽屉必须先关掉：两层动画叠在一起会看到抽屉从新页面上滑过去。
      expect(
        find.byKey(const ValueKey<String>('profile-drawer')),
        findsNothing,
      );
    });

    // V20：流水明细、复盘、通用设置三项与底部 tab 完全重复，已从抽屉撤走。
    // 重复入口的代价不是占地方，是两个入口长出不同的肌肉记忆 ——
    // 一直从抽屉进流水页的人，永远发现不了底部第二个 tab 的批量选择。
    testWidgets('抽屉里不再有与底部 tab 重复的三项', (WidgetTester tester) async {
      await pumpDashboard(tester);
      await openDrawer(tester);

      for (final String gone in <String>[
        'drawer-transactions',
        'drawer-analytics',
        'drawer-settings',
      ]) {
        expect(
          find.byKey(ValueKey<String>(gone)),
          findsNothing,
          reason: gone + ' 与底部 tab 重复，应该已经撤走',
        );
      }
      // 「回到本月」与胶囊中央的记一笔也不重复了：它留在抽屉里。
      expect(
          find.byKey(const ValueKey<String>('drawer-today')), findsOneWidget);
    });

    testWidgets('抽屉顶部是概览卡：资产结余 + 本月支出', (WidgetTester tester) async {
      await pumpDashboard(tester);
      await openDrawer(tester);

      // 数没到时画两个连字符，不能画 0.00 —— 先显示 0.00 再跳成真实金额，
      // 读起来是「刚才余额是零」，那是错的。
      expect(
        find.byKey(const ValueKey<String>('drawer-balance')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('drawer-expense')),
        findsOneWidget,
      );
      // 抽屉背后的首页摘要卡上也有同样的标签，所以这里只要求出现。
      expect(find.text('资产结余'), findsWidgets);
      expect(find.text('本月支出'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ProfileDrawer.widthOf 与屏宽成比例且有上限', (
      WidgetTester tester,
    ) async {
      // 先按 800 宽取一次，再按 1200 宽取一次。
      // 注意必须先 pumpWidget 让 MediaQuery 落地，再读 widthOf ——
      // 在 build 之外直接读会拿到上一帧的尺寸。
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Future<double> measure(double width) async {
        tester.view.physicalSize = Size(width, 800);
        late double value;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (BuildContext context) {
                value = ProfileDrawer.widthOf(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        return value;
      }

      // 400 * 0.66 = 264，还在比例区间里。
      expect(await measure(400), closeTo(264, 1.0));
      // 800 * 0.66 = 528、1200 * 0.66 = 792，都必须被 320 的上限截住。
      expect(await measure(800), 320.0);
      expect(await measure(1200), 320.0);
    });
  });

  group('抽屉外观切换', () {
    // V28：换主题的真实时机是「晚上被白屏晃一下」或「白天户外看不清」。
    // 那一刻手已经在抽屉里，让人再点进设置翻到外观、再退回来是三次跳转。
    // 守三条线：三档都在、点完读的是同一个 provider、落盘是真的写进去了。
    Future<InMemorySecureKeyValueStore> pumpWithStore(
      WidgetTester tester,
    ) async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            databaseProvider.overrideWithValue(database),
            secureKeyValueStoreProvider.overrideWithValue(store),
          ],
          child:
              MaterialApp(theme: AppTheme.dark, home: const DashboardScreen()),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('dashboard-avatar')));
      await _settle(tester);
      return store;
    }

    testWidgets('抽屉底部三档齐全，且默认选中跟随系统', (WidgetTester tester) async {
      await pumpWithStore(tester);

      for (final String key in <String>[
        'drawer-theme-system',
        'drawer-theme-light',
        'drawer-theme-dark',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget,
            reason: key + ' 应该在抽屉底部常驻');
      }
      expect(find.text('跟随系统'), findsOneWidget);
      expect(find.text('白天'), findsOneWidget);
      expect(find.text('黑夜'), findsOneWidget);

      // 没存过偏好时读出来必须落在 system —— 按系统走是唯一不让用户
      // 觉得「这应用自作主张」的默认。
      expect(ThemeModeNotifier.decode(null), ThemeMode.system);
    });

    testWidgets('点「白天」写入 light，点「黑夜」写入 dark', (WidgetTester tester) async {
      final InMemorySecureKeyValueStore store = await pumpWithStore(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('drawer-theme-light')));
      await _settle(tester);
      expect(
        await store.read(ThemeModeNotifier.storageKey),
        ThemeModeNotifier.encode(ThemeMode.light),
        reason: '点了白天必须真的落盘，不能只改内存里的 state',
      );

      await tester.tap(find.byKey(const ValueKey<String>('drawer-theme-dark')));
      await _settle(tester);
      expect(
        await store.read(ThemeModeNotifier.storageKey),
        ThemeModeNotifier.encode(ThemeMode.dark),
      );
    });

    testWidgets('切换条固定在列表之外，滚到底也还在', (WidgetTester tester) async {
      await pumpWithStore(tester);

      // 切换条挂在 Expanded(ListView) 之外，是 Column 的固定成员 ——
      // 用「滚动前后位置不变」来证：跟着滚的控件会往上跑。
      final Finder light =
          find.byKey(const ValueKey<String>('drawer-theme-light'));
      final double before = tester.getCenter(light).dy;

      await tester.drag(
        find.byKey(const ValueKey<String>('drawer-scroll')),
        const Offset(0, -320),
      );
      await _settle(tester);

      expect(tester.getCenter(light).dy, closeTo(before, 0.5));
      expect(light, findsOneWidget);
    });
  });
}
