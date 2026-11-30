import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/glass_effect_provider.dart';
import 'package:ledger/app/home_shell.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/analytics/presentation/providers/analytics_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/filter_providers.dart';
import 'package:ledger/shared/widgets/app_toast.dart';

/// V23 / P7：毛玻璃开关的四条守线。
///
/// 1. 没设过就是「玻璃生效」—— 这一版的设计重点就是它；
/// 2. 开关先落盘再改 state，落盘失败不假装切了；
/// 3. [GlassScope] 默认 true：测试里直接 pump 一个片段也该按设计稿画；
/// 4. 关掉之后底栏的雾化带整条消失、提示条退回实底。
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
  late InMemorySecureKeyValueStore store;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    store = InMemorySecureKeyValueStore();
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<ProviderContainer> container() async {
    final ProviderContainer c = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(database),
        secureKeyValueStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('减弱透明效果开关', () {
    test('没设过时是关着（玻璃生效）', () async {
      final ProviderContainer c = await container();
      final bool reduced = await c.read(reduceTransparencyProvider.future);
      expect(reduced, isFalse);
      expect(store.snapshot, isEmpty);
    });

    test('打开后落盘成 1，重新读盘还是打开', () async {
      final ProviderContainer c = await container();
      await c.read(reduceTransparencyProvider.future);
      await c.read(reduceTransparencyProvider.notifier).setEnabled(true);

      expect(
        store.snapshot[ReduceTransparencyNotifier.storageKey],
        '1',
      );
      expect(c.read(reduceTransparencyProvider).valueOrNull, isTrue);

      final ProviderContainer reopened = await container();
      expect(await reopened.read(reduceTransparencyProvider.future), isTrue);
    });

    test('关掉后落盘成 0', () async {
      final ProviderContainer c = await container();
      await c.read(reduceTransparencyProvider.future);
      await c.read(reduceTransparencyProvider.notifier).setEnabled(true);
      await c.read(reduceTransparencyProvider.notifier).setEnabled(false);
      expect(
        store.snapshot[ReduceTransparencyNotifier.storageKey],
        '0',
      );
    });
  });

  group('GlassScope', () {
    testWidgets('没有壳时默认按玻璃生效画', (WidgetTester tester) async {
      late bool seen;
      await tester.pumpWidget(
        Builder(
          builder: (BuildContext context) {
            seen = GlassScope.of(context);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(seen, isTrue);
    });

    testWidgets('enabled: false 往下传成 false', (WidgetTester tester) async {
      late bool seen;
      await tester.pumpWidget(
        GlassScope(
          enabled: false,
          child: Builder(
            builder: (BuildContext context) {
              seen = GlassScope.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(seen, isFalse);
    });
  });

  group('底栏雾化带', () {
    Future<void> pumpShell(
      WidgetTester tester, {
      required bool reduceTransparency,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            databaseProvider.overrideWithValue(database),
            secureKeyValueStoreProvider.overrideWithValue(store),
          ],
          child: GlassScope(
            enabled: !reduceTransparency,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: const HomeShell(),
            ),
          ),
        ),
      );
      await _settle(tester);
    }

    testWidgets('玻璃生效时有一条雾化带，且没有任何报错', (WidgetTester tester) async {
      await pumpShell(tester, reduceTransparency: false);

      expect(
        find.byKey(const ValueKey<String>('home-tab-scrim')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('关掉透明后雾化带整条消失，胶囊仍在上', (WidgetTester tester) async {
      await pumpShell(tester, reduceTransparency: true);

      expect(
        find.byKey(const ValueKey<String>('home-tab-scrim')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('当前页那格带一层药丸底', (WidgetTester tester) async {
      await pumpShell(tester, reduceTransparency: false);

      expect(
        find.byKey(const ValueKey<String>('home-tab-pill-home-tab-home')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('home-tab-pill-home-tab-chat')),
        findsNothing,
      );
    });
  });

  group('提示条', () {
    Future<void> pumpToast(
      WidgetTester tester, {
      required bool glass,
    }) async {
      await tester.pumpWidget(
        GlassScope(
          enabled: glass,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => AppToast.info(context, '已保存'),
                    child: const Text('弹'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('弹'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('玻璃开启时提示条走一层模糊', (WidgetTester tester) async {
      await pumpToast(tester, glass: true);
      expect(find.byKey(const ValueKey<String>('app-toast')), findsOneWidget);
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('关掉透明后提示条退回实底，不再付模糊', (WidgetTester tester) async {
      await pumpToast(tester, glass: false);
      expect(find.byKey(const ValueKey<String>('app-toast')), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('批量态收起底栏', () {
    testWidgets('选中任意一笔后整条悬浮胶囊撤走，清空后回来', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ProviderContainer c = await container();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: HomeShell()),
        ),
      );
      await _settle(tester);

      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsOneWidget,
      );

      // 【V53 判据变了】现在要「在批量模式里」且「确实选中了东西」两件事
      // 同时成立才收起底栏：只看选中集合的话，在流水里点一次全选再切到
      // 别的 tab，集合仍非空，底栏就永远不回来了。
      //
      // 批量只可能发生在「复盘 → 流水」这一格，所以先切过去（壳层会按
      // 「不在那一格」清掉批量态，不先切就立不起来）。
      await tester
          .tap(find.byKey(const ValueKey<String>('home-tab-analytics')));
      await _settle(tester);
      c.read(analyticsSegmentProvider.notifier).select(AnalyticsSegment.ledger);
      await _settle(tester);
      c.read(batchModeProvider.notifier).set(true);
      c.read(batchSelectionProvider.notifier).toggle('tx-1');
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('home-tab-scrim')),
        findsNothing,
      );

      c.read(batchSelectionProvider.notifier).clear();
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsOneWidget,
      );
    });

    // 【V53 回归】用户报障的原场景：流水里点全选，不选任何一笔，直接切
    // 到别的页 —— 底栏必须跟着回来，而不是整条消失到下次进流水为止。
    testWidgets('全选后离开流水段，底栏回来且批量态被清掉', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ProviderContainer c = await container();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: HomeShell()),
        ),
      );
      await _settle(tester);

      // 模拟「在复盘 → 流水里点了全选」：先切到那一格，再立起模式与集合。
      await tester
          .tap(find.byKey(const ValueKey<String>('home-tab-analytics')));
      await _settle(tester);
      c.read(analyticsSegmentProvider.notifier).select(AnalyticsSegment.ledger);
      await _settle(tester);
      c.read(batchModeProvider.notifier).set(true);
      c
          .read(batchSelectionProvider.notifier)
          .selectAll(<String>['tx-1', 'tx-2']);
      await _settle(tester);
      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsNothing,
      );

      // 把分段切回「总览」—— 等价于离开流水这一格，且不需要点底栏
      // （底栏此刻是收起的，点不到）。这正是用户报障里「切走之后」的最小形态。
      c
          .read(analyticsSegmentProvider.notifier)
          .select(AnalyticsSegment.overview);
      await _settle(tester);

      expect(c.read(batchModeProvider), isFalse);
      expect(c.read(batchSelectionProvider), isEmpty);
      expect(
        find.byKey(const ValueKey<String>('home-tab-home')),
        findsOneWidget,
      );
    });
  });
}
