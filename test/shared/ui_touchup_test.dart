import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/glass_effect_provider.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/webdav_client_adapter.dart';
import 'package:ledger/core/network/webdav_service.dart';
import 'package:ledger/core/utils/amount_input_controller.dart';
import 'package:ledger/features/transactions/presentation/screens/add_transaction_screen.dart';
import 'package:ledger/shared/utils/feedback_helper.dart';
import 'package:ledger/shared/widgets/app_toast.dart';
import 'package:ledger/shared/widgets/custom_keypad.dart';
import 'package:ledger/shared/widgets/empty_state_widget.dart';

/// 指令 16：UI 触感与视觉润色的回归测试。
///
/// 这一批守的是四件很容易「改一处崩一处」的事：
/// 1. 云端保留策略改成「定期 10 / 快照 3 分账」后，两类不再互相挤占名额；
/// 2. 深色模式下键盘与记账页能正常渲染（不溢出、不崩）；
/// 3. 统一空态与统一 Toast 的形状稳定（它们被四个页面共用，改坏一处就是四处崩）；
/// 4. 触感反馈在桌面 / Web / 关闭状态下必须静默 —— 主链路不能因为震动失败而报错。
///
/// 只够 prune 用的最小假客户端：远端就是一张文件表。
class _FakeRemote implements WebDavClientAdapter {
  @override
  String baseUri = 'https://dav.jianguoyun.com/dav/';

  final Map<String, Uint8List> files = <String, Uint8List>{};
  final List<String> calls = <String>[];

  @override
  Future<void> ping() async {
    calls.add('ping');
  }

  @override
  Future<List<WebDavRemoteEntry>> list(String path) async {
    calls.add('list:$path');
    final List<WebDavRemoteEntry> entries = <WebDavRemoteEntry>[];
    for (final MapEntry<String, Uint8List> entry in files.entries) {
      final int slash = entry.key.lastIndexOf('/');
      final String parent = entry.key.substring(0, slash);
      if (parent != path) continue;
      entries.add(WebDavRemoteEntry(
        name: entry.key.substring(slash + 1),
        path: entry.key,
        isDirectory: false,
        sizeBytes: entry.value.length,
      ));
    }
    return entries;
  }

  @override
  Future<void> ensureDirectory(String path) async {
    calls.add('mkdir:$path');
  }

  @override
  Future<void> writeBytes(String path, Uint8List data) async {
    calls.add('write:$path');
    files[path] = Uint8List.fromList(data);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    final Uint8List? stored = files[path];
    if (stored == null) throw StateError('404 $path');
    return stored;
  }

  @override
  Future<void> remove(String path) async {
    calls.add('remove:$path');
    files.remove(path);
  }

  @override
  Future<void> downloadTo(String path, String localPath) async {
    throw UnimplementedError();
  }
}

/// 往假远端塞 [standard] 份定期备份与 [safety] 份救命快照。
///
/// 时间刻意分开两段（定期 20:00 起、快照 20:30 起），这样「最旧的两份」
/// 在两类里分别是谁一目了然，断言不用算偏移。
void _seed(
  _FakeRemote remote, {
  required int standard,
  required int safety,
}) {
  final DateTime start = DateTime(2026, 11, 28, 20, 0, 0);
  for (int i = 0; i < standard; i++) {
    final String name =
        WebDavService.formatBackupFileName(start.add(Duration(minutes: i)));
    remote.files['${WebDavService.backupsDir}/$name'] =
        Uint8List.fromList(<int>[1, 2, 3]);
  }
  for (int i = 0; i < safety; i++) {
    final String name = WebDavService.formatSafetyBackupFileName(
      start.add(Duration(minutes: 30 + i)),
    );
    remote.files['${WebDavService.backupsDir}/$name'] =
        Uint8List.fromList(<int>[4, 5, 6]);
  }
}

List<String> _names(_FakeRemote remote) =>
    remote.files.keys.map((String path) => path.split('/').last).toList();

List<String> _standardNames(_FakeRemote remote) => _names(remote)
    .where((String n) => !WebDavService.isSafetyBackup(n))
    .toList()
  ..sort();

List<String> _safetyNames(_FakeRemote remote) =>
    _names(remote).where(WebDavService.isSafetyBackup).toList()..sort();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUpAll(() {
    // NoIsolate 版本：testWidgets 的 FakeAsync 永远等不到独立 isolate 的真实 I/O。
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 12}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  // ------------------------------------------------------------------ 保留策略

  group('pruneOldBackups：定期备份与救命快照分账', () {
    test('12 份定期 + 5 份快照 → 定期留 10、快照留 3', () async {
      final _FakeRemote remote = _FakeRemote();
      _seed(remote, standard: 12, safety: 5);
      final WebDavService service = WebDavService(
        client: remote,
        clock: () => DateTime(2026, 11, 28, 23, 0, 0),
      );

      final List<String> deleted = await service.pruneOldBackups();

      // 定期超 2 份、快照超 2 份，一共删 4 份。
      expect(deleted.length, 4);
      expect(_standardNames(remote).length, 10);
      expect(_safetyNames(remote).length, 3);
      // 留下的必须是最新的：最旧的两份定期（20:00 / 20:01）已经不在。
      expect(
        _standardNames(remote).contains('ledger-20261128-200000.enc'),
        isFalse,
      );
      expect(
        _standardNames(remote).contains('ledger-20261128-200100.enc'),
        isFalse,
      );
      expect(
        _safetyNames(remote)
            .contains('safety-before-restore-20261128-203000.enc'),
        isFalse,
      );
      expect(
        _safetyNames(remote)
            .contains('safety-before-restore-20261128-203100.enc'),
        isFalse,
      );
    });

    test('定期备份满额也不会挤掉救命快照', () async {
      final _FakeRemote remote = _FakeRemote();
      // 11 份定期（超 1）+ 3 份快照（刚好满额）。
      _seed(remote, standard: 11, safety: 3);
      final WebDavService service = WebDavService(
        client: remote,
        clock: () => DateTime(2026, 11, 28, 23, 0, 0),
      );

      final List<String> deleted = await service.pruneOldBackups();

      expect(deleted.length, 1);
      expect(WebDavService.isSafetyBackup(deleted.single), isFalse);
      expect(_standardNames(remote).length, 10);
      expect(_safetyNames(remote).length, 3);
      // 快照一份都没动。
      expect(
        _safetyNames(remote),
        <String>[
          'safety-before-restore-20261128-203000.enc',
          'safety-before-restore-20261128-203100.enc',
          'safety-before-restore-20261128-203200.enc',
        ],
      );
    });

    test('keep 参数把两类压到同一额度（旧调用方式仍可用）', () async {
      final _FakeRemote remote = _FakeRemote();
      _seed(remote, standard: 5, safety: 4);
      final WebDavService service = WebDavService(
        client: remote,
        clock: () => DateTime(2026, 11, 28, 23, 0, 0),
      );

      final List<String> deleted = await service.pruneOldBackups(keep: 2);

      expect(_standardNames(remote).length, 2);
      expect(_safetyNames(remote).length, 2);
      expect(deleted.length, 3 + 2);
    });

    test('额度小于 1 时抛 ArgumentError', () async {
      final WebDavService service = WebDavService(client: _FakeRemote());
      await expectLater(
        service.pruneOldBackups(keepStandard: 0),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        service.pruneOldBackups(keepSafety: 0),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  // -------------------------------------------------------------------- 主题

  group('深色主题色阶', () {
    test('深色不描边：卡片 / 弹窗 / 底部弹层只靠色阶分层', () {
      final ThemeData dark = AppTheme.dark;
      expect(dark.colorScheme.brightness, Brightness.dark);

      // 深色下描边是一条脏线：一像素灰压在 #0F1115 上，边角会发毛。
      // 分层改用「底色 → 卡片 → 卡片高一级」三档亮度差。
      final RoundedRectangleBorder cardShape =
          dark.cardTheme.shape! as RoundedRectangleBorder;
      expect(cardShape.side, BorderSide.none);
      expect(dark.cardTheme.color, const Color(0xFF1C1C1E));
      expect(dark.cardTheme.elevation, 0);

      final RoundedRectangleBorder dialogShape =
          dark.dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialogShape.side, BorderSide.none);
      expect(dark.dialogTheme.elevation, 0);

      final RoundedRectangleBorder sheetShape =
          dark.bottomSheetTheme.shape! as RoundedRectangleBorder;
      expect(sheetShape.side, BorderSide.none);
      expect(dark.bottomSheetTheme.backgroundColor, const Color(0xFF1C1C1E));

      // 键盘两级色阶：按键 #23262F，按下 #2E323C。
      expect(AppTheme.keypadKeyColor(Brightness.dark), const Color(0xFF2C2C2E));
      expect(
        AppTheme.keypadPressedColor(Brightness.dark),
        const Color(0xFF3A3A3C),
      );
      // 浅色不能跟着变黑：同两个函数在两套主题下必须给出不同值。
      expect(
        AppTheme.keypadKeyColor(Brightness.light),
        isNot(const Color(0xFF2C2C2E)),
      );
    });
  });

  // ---------------------------------------------------------------- 深色渲染

  group('深色模式渲染', () {
    testWidgets('CustomKeypad 在深色下不溢出，按键底色走 #23262F',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final AmountInputController controller = AmountInputController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: CustomKeypad(controller: controller),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey<String>('keypad-7')), findsOneWidget);

      final Finder key = find.byKey(const ValueKey<String>('keypad-7'));
      final AnimatedContainer box = tester.widget<AnimatedContainer>(
        find
            .descendant(of: key, matching: find.byType(AnimatedContainer))
            .first,
      );
      final BoxDecoration decoration = box.decoration! as BoxDecoration;
      expect(decoration.color, const Color(0xFF2C2C2E));
    });

    testWidgets('AddTransactionScreen 在深色 + 窄屏下渲染无溢出',
        (WidgetTester tester) async {
      // 390x844 是 iPhone 14 的逻辑尺寸：真实的窄屏下限。
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const AddTransactionScreen(),
          ),
        ),
      );
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AmountDisplayBar), findsOneWidget);
      // 默认是折叠态：首屏留给分类 / 账户 / 备注，键盘不占位。
      expect(find.byKey(const ValueKey<String>('amount-bar')), findsOneWidget);
      // 浮层为了滑入动画必须常驻在树里，所以这里不能断 findsNothing，
      // 要断「在屏幕外 / 被 IgnorePointer 挡住，点不到」。
      expect(find.byKey(const ValueKey<String>('keypad-primary')).hitTestable(),
          findsNothing);
      // 压暗层（A5）常驻在树里，只能从透明度看它有没有跟上键盘。
      // 折叠态必须是 0：不然首屏就蒙着一层灰。
      expect(
        tester
            .widget<AnimatedOpacity>(
                find.byKey(const ValueKey<String>('add-tx-pad-dim')))
            .opacity,
        0.0,
      );
      // 提交按钮常驻在底部，不随键盘折叠消失 —— 它才是落库的唯一出口。
      expect(
          find.byKey(const ValueKey<String>('add-tx-submit')), findsOneWidget);

      // 点金额条展开：键盘从底部滑上来，主键「=」变得可点。
      await tester.tap(find.byKey(const ValueKey<String>('amount-bar')));
      await settle(tester);
      expect(find.byKey(const ValueKey<String>('keypad-primary')).hitTestable(),
          findsOneWidget);
      expect(
        tester
            .widget<AnimatedOpacity>(
                find.byKey(const ValueKey<String>('add-tx-pad-dim')))
            .opacity,
        1.0,
        reason: '键盘浮上来，压暗跟着到满 —— 它和面板走同一条时间线',
      );
    });
  });

  // ---------------------------------------------------------------- 统一空态

  group('EmptyStateWidget', () {
    testWidgets('展示图标 / 标题 / 提示 / 快捷动作，点击回调生效', (WidgetTester tester) async {
      int taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyStateWidget(
              icon: Icons.receipt_long_outlined,
              title: '还没有流水',
              hint: '点下面记一笔',
              actionLabel: '去记一笔',
              onAction: () => taps++,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('还没有流水'), findsOneWidget);
      expect(find.text('点下面记一笔'), findsOneWidget);
      expect(find.byIcon(Icons.receipt_long_outlined), findsOneWidget);

      await tester.tap(find.text('去记一笔'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('compact 空态不给按钮（避免和 FAB 打架）', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyStateWidget(
              icon: Icons.account_balance_wallet_outlined,
              title: '还没有启用的账户',
              hint: '点右下角新建一个',
              compact: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('还没有启用的账户'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('超长文案不溢出（空态也要防摔）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyStateWidget(
              icon: Icons.search_off_rounded,
              title: '没有找到符合条件的流水，换个关键词或者清掉筛选试试',
              hint: '筛选条件叠得越多，能匹配到的流水就越少；'
                  '可以先清掉账户与项目筛选，再按关键词搜索。',
              actionLabel: '清空筛选条件',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });

  // ------------------------------------------------------------------- Toast

  group('AppToast', () {
    testWidgets('浮动弹出、连续调用顶掉上一条、2 秒后自动收起', (WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                ctx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      AppToast.success(ctx, '已记账 ￥12.00');
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('app-toast')), findsOneWidget);
      expect(find.text('已记账 ￥12.00'), findsOneWidget);

      AppToast.info(ctx, '第二条');
      await tester.pump();
      expect(find.text('第二条'), findsOneWidget);
      // 顶掉而不是排队：屏幕上同一时刻只有一条。
      expect(find.text('已记账 ￥12.00'), findsNothing);

      // 收起是「定时器 + 退场动画」两段，pumpAndSettle 只等动画不等定时器，
      // 所以这里按 200ms 一格往前推，直到那条提示真的消失。
      for (int i = 0; i < 40 && find.text('第二条').evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pumpAndSettle();
      expect(find.text('第二条'), findsNothing);
    });

    // 【V23 / P4】提示条默认走毛玻璃：SnackBar 自己的底色必须是透明的，
    // 否则那层 BackdropFilter 等于糊在一块不透明板上，什么也看不见。
    testWidgets('默认（玻璃生效）时 SnackBar 自己是不透明的板之外的透明层',
        (WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                ctx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      AppToast.error(ctx, '上传失败：网络不可用');
      await tester.pump();

      final SnackBar bar = tester.widget<SnackBar>(
        find.byKey(const ValueKey<String>('app-toast')),
      );
      expect(bar.backgroundColor, Colors.transparent);
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(bar.behavior, SnackBarBehavior.floating);
      expect(bar.duration, const Duration(seconds: 2));
      expect(bar.elevation, 0);
    });

    // 关掉透明效果之后退回原来那条实底提示：深色下走 surfaceContainerHighest，
    // 与页面差一档，不会糊成一片。
    testWidgets('减弱透明效果后，深色底走 surfaceContainerHighest',
        (WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        GlassScope(
          enabled: false,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) {
                  ctx = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );

      AppToast.error(ctx, '上传失败：网络不可用');
      await tester.pump();

      final SnackBar bar = tester.widget<SnackBar>(
        find.byKey(const ValueKey<String>('app-toast')),
      );
      expect(
        bar.backgroundColor,
        AppTheme.dark.colorScheme.surfaceContainerHighest,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(bar.behavior, SnackBarBehavior.floating);
      expect(bar.duration, const Duration(seconds: 2));
      expect(bar.elevation, 0);
    });
  });

  // ---------------------------------------------------------------- 触感反馈

  group('FeedbackHelper', () {
    tearDown(() {
      FeedbackHelper.enabled = true;
    });

    test('关闭时完全静默（不抛异常）', () {
      FeedbackHelper.enabled = false;
      FeedbackHelper.tap();
      FeedbackHelper.success();
      FeedbackHelper.warning();
    });

    test('开启时调用不抛异常（桌面 / Web 由内部平台判断拦掉）', () {
      FeedbackHelper.enabled = true;
      FeedbackHelper.tap();
      FeedbackHelper.success();
      FeedbackHelper.warning();
    });
  });
}
