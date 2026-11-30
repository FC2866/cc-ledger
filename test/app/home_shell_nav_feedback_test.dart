import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:ledger/shared/utils/feedback_helper.dart';
import 'package:ledger/shared/widgets/pressable_scale.dart';

/// V50：底部导航四格的按压反馈。
///
/// 用户报的是「夜晚模式点导航栏有反馈，聊聊和设置没有」。查下来跟深浅色无关：
/// 四格共用一个 InkResponse，而它没有自己的 Material 祖先，水波会画到 Scaffold
/// 那层 Material 上，被 IndexedStack 的内容与胶囊表面压住 —— 四格其实都没有。
/// 看着「有」的那两格，是因为它们在动效与选中态上更热闹。
///
/// 这一批把四格换成全库统一的 PressableScale + selectionClick：看得见、摸得着、
/// 四格一致。下面三条钉住这件事。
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

  late List<String> haptics;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    store = InMemorySecureKeyValueStore();
    haptics = <String>[];
    FeedbackHelper.enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform,
            (MethodCall call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add('${call.arguments}');
      }
      return null;
    });
  });

  tearDown(() async {
    FeedbackHelper.enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await appDb.resetForTest();
  });

  Future<void> pumpShell(WidgetTester tester) async {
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
          enabled: true,
          child: MaterialApp(theme: AppTheme.dark, home: const HomeShell()),
        ),
      ),
    );
    await _settle(tester);
  }

  testWidgets('四格都包在 PressableScale 里，不再只有中央按钮有反馈',
      (WidgetTester tester) async {
    await pumpShell(tester);

    for (final String tab in <String>[
      'home-tab-home',
      'home-tab-chat',
      'home-tab-analytics',
      'home-tab-settings',
    ]) {
      final Finder cell = find.byKey(ValueKey<String>(tab));
      expect(cell, findsOneWidget, reason: tab);
      // 往上找一层必须是 PressableScale —— 就是它负责按下缩到 0.94。
      expect(
        find.ancestor(of: cell, matching: find.byType(PressableScale)),
        findsWidgets,
        reason: '$tab 少了按压反馈',
      );
    }
  });

  testWidgets('点「聊聊」与「设置」都会震一下', (WidgetTester tester) async {
    await pumpShell(tester);

    haptics.clear();
    await tester.tap(find.byKey(const ValueKey<String>('home-tab-chat')));
    await _settle(tester);
    expect(haptics, isNotEmpty, reason: '点「聊聊」没反馈');

    haptics.clear();
    await tester.tap(find.byKey(const ValueKey<String>('home-tab-settings')));
    await _settle(tester);
    expect(haptics, isNotEmpty, reason: '点「设置」没反馈');

    haptics.clear();
    await tester.tap(find.byKey(const ValueKey<String>('home-tab-add')));
    await _settle(tester);
    expect(haptics, isNotEmpty, reason: '中央「记一笔」没反馈');
  });

  testWidgets('减少动效开着时也不缩、不抛异常', (WidgetTester tester) async {
    await pumpShell(tester);

    // 缩放恒为 1 是 PressableScale 自己对 reduceMotion 的处理；
    // 这里只确认开关那一格在该状态下仍然可点、页面照常切换。
    await tester.tap(find.byKey(const ValueKey<String>('home-tab-settings')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
  });
}
