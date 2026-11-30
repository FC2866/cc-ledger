import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/entry_fade.dart';

/// 入场动效的契约。
///
/// 这个组件最容易坏在两件事上：一是动画永不结束（列表里挂循环动画，
/// pumpAndSettle 会一直等下去）；二是越界的行也在演入场（滚到第 20 行还在
/// 逐项浮上来，读起来像页面在抖）。
///
/// 注意：MaterialApp 的路由本身也带 FadeTransition，所以所有查找都必须
/// 限定在目标 key 的祖先链上，否则数到的是路由转场那几层。
void main() {
  Future<void> pumpFade(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: child),
      ),
    );
  }

  /// 读包住某个 key 的最内层 FadeTransition 的不透明度。
  ///
  /// 用 ancestor 不用 descendant：FadeTransition 是 child 的祖先，
  /// 找子树只会找到 0 个。取 first 是因为外面还套着路由自己的淡入。
  double opacityAround(WidgetTester tester, String key) {
    final Finder fade = find.ancestor(
      of: find.byKey(ValueKey<String>(key)),
      matching: find.byType(FadeTransition),
    );
    expect(fade, findsWidgets);
    return tester.widget<FadeTransition>(fade.first).opacity.value;
  }

  testWidgets('首帧是透明的，跑完完全不透明', (WidgetTester tester) async {
    await pumpFade(
      tester,
      const EntryFade(
        index: 0,
        child: SizedBox(key: ValueKey<String>('row'), height: 40),
      ),
    );

    // pumpWidget 之后控制器刚 forward，还没走帧 —— 这时应当是 0。
    expect(opacityAround(tester, 'row'), 0.0);

    await tester.pump(AppTheme.motionBase);
    expect(opacityAround(tester, 'row'), 1.0);
  });

  testWidgets('递延让第 3 项比第 0 项晚开始', (WidgetTester tester) async {
    await pumpFade(
      tester,
      const Column(
        children: <Widget>[
          EntryFade(
            index: 0,
            child: SizedBox(key: ValueKey<String>('row0'), height: 40),
          ),
          EntryFade(
            index: 3,
            child: SizedBox(key: ValueKey<String>('row3'), height: 40),
          ),
        ],
      ),
    );

    await tester.pump(const Duration(milliseconds: 16));
    // 第 0 项已经开始淡入，第 3 项还在 Interval 的空白段里。
    expect(opacityAround(tester, 'row0'), greaterThan(0.0));
    expect(opacityAround(tester, 'row3'), 0.0);
  });

  testWidgets('超过 maxStagger 的项不演入场，直接可见', (WidgetTester tester) async {
    await pumpFade(
      tester,
      const EntryFade(
        index: EntryFade.maxStagger + 1,
        child: SizedBox(key: ValueKey<String>('row'), height: 40),
      ),
    );

    // 直接返回 child：EntryFade 内部不再挂 FadeTransition。
    // 只能往下找 —— 往上找会撞到 MaterialApp 路由自己那几层淡入。
    expect(
      find.descendant(
        of: find.byType(EntryFade),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey<String>('row')), findsOneWidget);
  });

  testWidgets('enabled: false 时不演入场', (WidgetTester tester) async {
    await pumpFade(
      tester,
      const EntryFade(
        index: 0,
        enabled: false,
        child: SizedBox(key: ValueKey<String>('row'), height: 40),
      ),
    );

    expect(
      find.descendant(
        of: find.byType(EntryFade),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
  });

  testWidgets('最长链路在 motionBase + 6 档内收敛，不会无限重绘', (WidgetTester tester) async {
    await pumpFade(
      tester,
      const EntryFade(
        index: EntryFade.maxStagger,
        child: SizedBox(key: ValueKey<String>('row'), height: 40),
      ),
    );

    final Duration longest =
        EntryFade.stagger * EntryFade.maxStagger + AppTheme.motionBase;
    await tester.pump(longest);
    // 再推一帧：ticker 的第一帧只用来对时，走完 duration 那一刻
    // 控制器还没把状态切成 completed，要下一帧才落定。
    await tester.pump(const Duration(milliseconds: 20));
    expect(opacityAround(tester, 'row'), 1.0);
    // 走完最长链路后 EntryFade 自己的动画必须是「已完成」状态。
    // 不用 tester.hasRunningAnimations：MaterialApp 的路由转场也算在里头，
    // 那条断言会因为无关的转场而失败。
    final FadeTransition fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.byKey(const ValueKey<String>('row')),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.isCompleted, isTrue);
  });
}
