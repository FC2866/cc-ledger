import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/utils/app_page_route.dart';

/// 全站页面转场（第二批 A1）的契约。
///
/// 转场是最容易「看起来没事、实际把返回手势弄坏」的地方，所以这里钉：
/// 时长跟 AppTheme 一套拍子、非 iOS 走平移 + 淡入且不缩放、
/// iOS 上必须把转场让给 Cupertino（系统侧滑返回长在那里面）、
/// 以及动画有限帧。
void main() {
  Widget home({TargetPlatform? platform}) => MaterialApp(
        theme: platform == null
            ? AppTheme.dark
            : AppTheme.dark.copyWith(platform: platform),
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey<String>('go'),
                onPressed: () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    builder: (BuildContext _) => const Scaffold(
                      body: Center(child: Text('第二页')),
                    ),
                  ),
                ),
                child: const Text('首页'),
              ),
            ),
          ),
        ),
      );

  testWidgets('时长与 AppTheme 同一套拍子，进出一致', (WidgetTester tester) async {
    final AppPageRoute<void> route = AppPageRoute<void>(
      builder: (BuildContext _) => const SizedBox.shrink(),
    );

    expect(route.transitionDuration, AppTheme.motionPage);
    expect(route.reverseTransitionDuration, AppTheme.motionPage);
  });

  testWidgets('推入后能到第二页，动画有限帧', (WidgetTester tester) async {
    await tester.pumpWidget(home());
    await tester.tap(find.byKey(const ValueKey<String>('go')));
    await tester.pumpAndSettle();

    expect(find.text('第二页'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('非 iOS：中途右移且半透明，终点回正、全不透明', (WidgetTester tester) async {
    await tester.pumpWidget(home(platform: TargetPlatform.android));
    await tester.tap(find.byKey(const ValueKey<String>('go')));
    // 停在中途看状态：动画跑完只剩终态，量不出「从哪儿来」。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 只看被测路由自己的转场（首页那条路由由主题的 pageTransitionsTheme 接管，
    // 它内部的缩放不归这里管）。
    final Finder page = find.text('第二页');
    final SlideTransition slide = tester.widget<SlideTransition>(
      find.ancestor(of: page, matching: find.byType(SlideTransition)).first,
    );
    final FadeTransition fade = tester.widget<FadeTransition>(
      find.ancestor(of: page, matching: find.byType(FadeTransition)).first,
    );

    expect(slide.position.value.dx, greaterThan(0), reason: '从右侧滑入');
    expect(
        slide.position.value.dx, lessThanOrEqualTo(AppPageRoute.enterFrom.dx));
    expect(fade.opacity.value, greaterThanOrEqualTo(AppPageRoute.enterOpacity));
    expect(fade.opacity.value, lessThan(1));

    await tester.pumpAndSettle();
    expect(find.text('第二页'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('iOS：转场交给 Cupertino，侧滑返回手势才在', (WidgetTester tester) async {
    await tester.pumpWidget(home(platform: TargetPlatform.iOS));
    await tester.tap(find.byKey(const ValueKey<String>('go')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byType(CupertinoPageTransition), findsWidgets);

    await tester.pumpAndSettle();
    expect(find.text('第二页'), findsOneWidget);
  });

  testWidgets('返回过程中页面不再变回半透明（返回闪烁）', (WidgetTester tester) async {
    await tester.pumpWidget(home(platform: TargetPlatform.android));
    await tester.tap(find.byKey(const ValueKey<String>('go')));
    await tester.pumpAndSettle();

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final Finder page = find.text('第二页');
    double opacityNow() => tester
        .widget<FadeTransition>(
          find.ancestor(of: page, matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;

    // 前 82% 的行程里页面必须始终是一张实心纸。旧实现（整个过程线性淡到 0）
    // 在这一刻已经是 50% 不透明，下面首页的卡片隔着半透明影印上来 ——
    // 用户看到的就是「返回时闪一下」。
    expect(opacityNow(), 1.0, reason: '返回途中前段必须保持不透明，不能整段淡');

    // 240ms 的最后 18%（约 43ms）才开始淡，前面一路实心。
    await tester.pump(const Duration(milliseconds: 70));
    expect(opacityNow(), 1.0, reason: '190ms 处仍应是不透明的');

    await tester.pump(const Duration(milliseconds: 20));
    final double tail = opacityNow();
    expect(tail, lessThan(1), reason: '进入末段后要淡出');
    expect(
      tail,
      greaterThan(0),
      reason: '末段是短淡出，不是直接闪断',
    );

    await tester.pump(const Duration(milliseconds: 15));
    // 末段要真正降到接近 0，否则页面被移除时会跳一下。
    expect(opacityNow(), lessThan(0.4), reason: '末段必须继续降到 0');

    await tester.pumpAndSettle();
    expect(find.text('第二页'), findsNothing);
  });

  testWidgets('返回回到首页，转场同样收敛', (WidgetTester tester) async {
    await tester.pumpWidget(home());
    await tester.tap(find.byKey(const ValueKey<String>('go')));
    await tester.pumpAndSettle();

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    expect(find.text('第二页'), findsNothing);
    expect(find.byKey(const ValueKey<String>('go')), findsOneWidget);
  });
}
